#define APEX_BVH_NO_MAIN
#include "bvh.cpp"
#include "multilevel.hpp"
#include <cassert>
#include <limits>
#include <chrono>
#include <iostream>
#include <stdexcept>
using apex_multi::Forest;
void require(bool ok){if(!ok)throw std::runtime_error("multilevel gate failed");}
struct Scene{std::vector<Box> boxes;std::vector<int> ids;int groups;};
Scene make(int n,int g,bool interleaved,double shift=0){
 Scene s{{},{},g};
 for(int i=0;i<n;++i){int id=interleaved?i%g:static_cast<int>(static_cast<long long>(i)*g/n);int p=interleaved?i/g:i-static_cast<int>((static_cast<long long>(id)*n+g-1)/g);
  double x=(id%14)*100.0+(p%20)*2.0+shift,y=(p%3)*0.125,z=(id/14)*100.0+(p/20)*2.0;
  s.boxes.push_back({x-guard,y-guard,z-guard,x+1+guard,y+(i%100?0.2:0.0)+guard,z+1+guard});s.ids.push_back(id);
 }return s;
}
void move_group(Scene& s,int group,double dx,double dz){for(std::size_t i=0;i<s.boxes.size();++i)if(s.ids[i]==group){auto& b=s.boxes[i];b[0]+=dx;b[3]+=dx;b[2]+=dz;b[5]+=dz;}}
bool same(const Result& a,const Result& b){return a.status==COMPLETE&&b.status==COMPLETE&&a.total==b.total&&a.culled==b.culled&&a.pairs==b.pairs;}
Result flat(const Scene& a,const Scene& b,int leaf=4){Tree ta(a.boxes,leaf),tb(b.boxes,leaf);return traverse_boxes(a.boxes,b.boxes,ta,tb,100000);}
void verify(const Scene& a,const Scene& b,const Forest& fa,const Forest& fb,int leaf,bool exhaustive){
 auto r=fa.candidates(fb),f=flat(a,b,leaf);require(same(r,f));
 if(exhaustive){std::vector<Pair> p;for(std::size_t i=0;i<a.boxes.size();++i)for(std::size_t j=0;j<b.boxes.size();++j)if(overlap(a.boxes[i],b.boxes[j]))p.emplace_back(i,j);require(p==r.pairs);}
}
long long median(std::vector<long long> a){std::sort(a.begin(),a.end());return a[a.size()/2];}
int main(){try{
 int cases=0,exhaustive=0,updates=0,invalid=0,budgets=0;std::uint64_t total=0,pairs=0;
 for(const auto& spec:std::vector<std::array<int,4>>{{1,1,1,0},{32,37,1,0},{32,37,4,1},{63,64,7,0},{48,48,24,1},{512,513,16,1},{28928,28928,98,0}}){
  int n=spec[0],m=spec[1],g=spec[2],leaf=4;auto a=make(n,g,spec[3]),b=make(m,g,spec[3],0.15);
  auto fa=Forest::build(a.boxes,a.ids,g,leaf),fb=Forest::build(b.boxes,b.ids,g,leaf);require(fa&&fb);
  bool small=static_cast<long long>(n)*m<=4096;verify(a,b,*fa,*fb,leaf,small);if(small)++exhaustive;
  auto r=fa->candidates(*fb);total+=r.total;pairs+=r.pairs.size();++cases;
  Forest::Update st;require(fb->update(b.boxes,st)&&st.changed==0&&st.reused==static_cast<std::size_t>(g)&&!st.top_changed);
  move_group(b,g-1,37.0,11.0);require(fb->update(b.boxes,st)&&st.changed==1&&st.reused==static_cast<std::size_t>(g-1)&&st.top_changed);verify(a,b,*fa,*fb,leaf,small);++updates;
  move_group(b,g-1,-37.0,-11.0);require(fb->update(b.boxes,st)&&st.changed==1);verify(a,b,*fa,*fb,leaf,small);++updates;
  for(int k=0;k<g;++k)move_group(b,k,0.25,0.125);require(fb->update(b.boxes,st)&&st.changed==static_cast<std::size_t>(g)&&st.reused==0&&st.top_changed);verify(a,b,*fa,*fb,leaf,small);++updates;
 }
 // Cross-component candidates cannot be assumed to share group IDs.
 auto ca=make(12,3,true),cb=make(12,3,true);auto fc=Forest::build(ca.boxes,ca.ids,3),fd=Forest::build(cb.boxes,cb.ids,3);require(fc&&fd);
 Forest::Update cross;move_group(cb,0,100,0);require(fd->update(cb.boxes,cross));verify(ca,cb,*fc,*fd,4,true);
 auto cross_result=fc->candidates(*fd);require(std::any_of(cross_result.pairs.begin(),cross_result.pairs.end(),[&](Pair p){return ca.ids[p.first]!=cb.ids[p.second];}));
 // A BLAS may change without changing its parent AABB. Still publish the new leaves.
 Scene inner{{Box{0,0,0,1,1,1},Box{2,0,0,3,1,1},Box{4,0,0,5,1,1}},{0,0,0},1};
 Scene probe{{Box{2,0,0,2.1,1,1}},{0},1};auto fi=Forest::build(inner.boxes,inner.ids,1),fp=Forest::build(probe.boxes,probe.ids,1);require(fi&&fp);
 require(fi->candidates(*fp).pairs.size()==1);inner.boxes[1][0]+=0.25;inner.boxes[1][3]+=0.25;require(fi->update(inner.boxes,cross)&&cross.changed==1&&!cross.top_changed);verify(inner,probe,*fi,*fp,4,true);require(fi->candidates(*fp).pairs.empty());
 auto a=make(32,4,true),b=make(37,4,true,0.15);auto fa=Forest::build(a.boxes,a.ids,4),fb=Forest::build(b.boxes,b.ids,4);require(fa&&fb);
 auto before=fa->candidates(*fb);auto bad=a.ids;bad[0]=-1;require(!Forest::build(a.boxes,bad,4));++invalid;bad=a.ids;bad[0]=4;require(!Forest::build(a.boxes,bad,4));++invalid;
 require(!Forest::build(a.boxes,a.ids,5));++invalid;bad.pop_back();require(!Forest::build(a.boxes,bad,4));++invalid;
 require(!Forest::build(a.boxes,a.ids,4,0));++invalid;require(!Forest::build({}, {},1));++invalid;
 Forest::Update st{777,888,true};auto box=a.boxes;box.pop_back();require(!fa->update(box,st)&&st.changed==777);++invalid;
 box=a.boxes;box[0][0]=box[0][3]+1;require(!fa->update(box,st)&&st.changed==777);++invalid;
 box=a.boxes;box[0][0]=std::numeric_limits<double>::quiet_NaN();require(!fa->update(box,st)&&st.changed==777);++invalid;require(same(before,fa->candidates(*fb)));
 for(auto r:{fa->candidates(*fb,1),fa->candidates(*fb,100000,1),fa->candidates(*fb,100000,2)}){require(r.status==BUDGET_EXCEEDED&&r.pairs.empty()&&r.total==0);++budgets;}
 require(fa->candidates(*fb,100000,1).visits==1&&fa->candidates(*fb,100000,2).visits==2);
 auto big_a=make(28928,98,false),big_b=make(28928,98,false,0.15);auto target=big_b;move_group(target,97,37,11);
 auto f1=Forest::build(big_a.boxes,big_a.ids,98),f2=Forest::build(big_b.boxes,big_b.ids,98);require(f1&&f2);
 Tree ta(big_a.boxes,4),tb(big_b.boxes,4);std::vector<long long> ft,mt,fq,mq;std::uint64_t check=0;
 auto now=[](){return std::chrono::steady_clock::now();};auto elapsed=[&](auto t){return std::chrono::duration_cast<std::chrono::microseconds>(now()-t).count();};
 for(int i=0;i<5;++i){auto& s=(i%2==0?target:big_b);auto one=[&]{auto t=now();require(refit_tree(tb.nodes,s.boxes,4,tb.nodes));ft.push_back(elapsed(t));t=now();auto r=traverse_boxes(big_a.boxes,s.boxes,ta,tb,100000);fq.push_back(elapsed(t));return r;};
  auto two=[&]{auto t=now();require(f2->update(s.boxes,st)&&st.changed==1&&st.reused==97);mt.push_back(elapsed(t));t=now();auto r=f1->candidates(*f2);mq.push_back(elapsed(t));return r;};
  Result x{INVALID},y{INVALID};if(i%2){y=two();x=one();}else{x=one();y=two();}require(same(x,y));check+=x.pairs.size();}
 std::cout<<"APEX_NATIVE_MULTILEVEL {\"cases\":"<<cases<<",\"exhaustive\":"<<exhaustive<<",\"updates\":"<<updates<<",\"invalid\":"<<invalid<<",\"budgets\":"<<budgets<<",\"targeted\":2,\"pairs\":"<<pairs<<",\"total\":"<<total<<",\"flat_refit_us\":"<<median(ft)<<",\"multi_refit_us\":"<<median(mt)<<",\"flat_query_us\":"<<median(fq)<<",\"multi_query_us\":"<<median(mq)<<",\"checksum\":"<<check<<"}\n";
 return cases==7&&exhaustive==5&&updates==21&&invalid==9&&budgets==3?0:1;
 }catch(const std::exception& e){std::cerr<<e.what()<<"\n";return 1;}}
