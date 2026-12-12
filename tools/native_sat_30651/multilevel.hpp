#pragma once
#include "refit.hpp"
#include <optional>
#include <atomic>
// Precomputed conservative boxes only. Group membership never changes on refit.
// Requires the homologated BVH types and operations from bvh.cpp.
namespace apex_multi {
// Optional strict shared budget for parallel read-only traversal.
// Reservations never exceed either cap. No cancellation depends on task order;
// callers discard all partial results if any reservation fails.
struct SharedBudget {
 const std::uint64_t visit_cap,pair_cap;
 std::atomic<std::uint64_t> visits{0},pairs{0};
 std::atomic<bool> stopped{false};
 SharedBudget(std::uint64_t v,std::uint64_t p):visit_cap(v),pair_cap(p){}
 bool reserve(std::atomic<std::uint64_t>& counter,std::uint64_t cap){
  if(stopped.load(std::memory_order_relaxed))return false;
  auto n=counter.load(std::memory_order_relaxed);
  while(n<cap){
   if(counter.compare_exchange_weak(n,n+1,std::memory_order_relaxed))return true;
  }
  stopped.store(true,std::memory_order_relaxed);return false;
 }
 bool visit(){return reserve(visits,visit_cap);}
 bool pair(){return reserve(pairs,pair_cap);}
};

struct Group {
 std::vector<int> ids;
 std::vector<Box> boxes;
 Tree tree;
 Group(std::vector<int> i,std::vector<Box> b,int leaf):ids(std::move(i)),boxes(std::move(b)),tree(boxes,leaf){}
};
class Forest {
 int leaf=4;
 std::size_t count=0;
 std::vector<Group> groups;
 std::vector<Box> bounds;
 std::optional<Tree> top;
 static bool valid(const std::vector<Box>& b){
  if(b.empty()||b.size()>100000)return false;
  for(const auto& x:b)for(int i=0;i<3;++i)if(!std::isfinite(x[i])||!std::isfinite(x[i+3])||x[i]>x[i+3]||std::abs(x[i])>20000||std::abs(x[i+3])>20000)return false;
  return true;
 }
 // One shared visit budget for both hierarchy levels. No partial candidates on failure.
 template<class Cull,class Hit>
 static bool walk(const Tree& a,const Tree& b,const std::vector<Box>& aa,const std::vector<Box>& bb,std::uint64_t& visits,std::uint64_t cap,Cull cull,Hit hit,SharedBudget* shared=nullptr){
  std::vector<Pair> stack{{0,0}};
  while(!stack.empty()){
   if(visits>=cap||(shared&&!shared->visit()))return false;
   auto p=stack.back();stack.pop_back();++visits;
   const auto& l=a.nodes[p.first];const auto& r=b.nodes[p.second];
   if(!overlap(l.box,r.box)){cull(l,r);continue;}
   bool la=l.left<0,lb=r.left<0;
   if(la&&lb){for(int i:l.ids)for(int j:r.ids)if(!hit(i,j,overlap(aa[i],bb[j])))return false;}
   else if(!la&&(lb||l.count>=r.count)){stack.emplace_back(l.right,p.second);stack.emplace_back(l.left,p.second);}
   else{stack.emplace_back(p.first,r.right);stack.emplace_back(p.first,r.left);}
  }
  return true;
 }
 public:
 struct Update {std::size_t changed=0,reused=0;bool top_changed=false;};
 static std::optional<Forest> build(const std::vector<Box>& boxes,const std::vector<int>& membership,int group_count,int leaf_size=4){
  if(!valid(boxes)||membership.size()!=boxes.size()||group_count<1||group_count>4096||static_cast<std::size_t>(group_count)>boxes.size()||leaf_size<1||leaf_size>32)return {};
  std::vector<std::vector<int>> ids(group_count);std::vector<std::vector<Box>> local(group_count);
  for(std::size_t i=0;i<boxes.size();++i){int g=membership[i];if(g<0||g>=group_count)return {};ids[g].push_back(static_cast<int>(i));local[g].push_back(boxes[i]);}
  Forest f;f.leaf=leaf_size;f.count=boxes.size();f.groups.reserve(group_count);f.bounds.reserve(group_count);
  for(int g=0;g<group_count;++g){if(ids[g].empty())return {};f.groups.emplace_back(std::move(ids[g]),std::move(local[g]),leaf_size);f.bounds.push_back(f.groups.back().tree.nodes[0].box);}
  f.top.emplace(f.bounds,leaf_size);return f;
 }
 bool update(const std::vector<Box>& boxes,Update& report){
  if(!top||boxes.size()!=count||!valid(boxes))return false;
  struct Pending {std::size_t index;std::vector<Box> boxes;std::vector<Node> nodes;};
  std::vector<Pending> staged;std::vector<Box> next_bounds=bounds;Update stats;
  for(std::size_t i=0;i<groups.size();++i){const auto& g=groups[i];bool changed=false;
   for(std::size_t k=0;k<g.ids.size();++k)if(boxes[g.ids[k]]!=g.boxes[k]){changed=true;break;}
   if(!changed){++stats.reused;continue;}
   Pending p{i,{},{}};p.boxes.reserve(g.ids.size());for(int id:g.ids)p.boxes.push_back(boxes[id]);
   if(!refit_tree(g.tree.nodes,p.boxes,leaf,p.nodes))return false;
   next_bounds[i]=p.nodes[0].box;staged.push_back(std::move(p));++stats.changed;
  }
  std::vector<Node> top_nodes;
  if(next_bounds!=bounds){if(!refit_tree(top->nodes,next_bounds,leaf,top_nodes))return false;stats.top_changed=true;}
  // All validation completed. Publish only changed BLAS and, if needed, TLAS.
  for(auto& p:staged){groups[p.index].boxes=std::move(p.boxes);groups[p.index].tree.nodes=std::move(p.nodes);}
  if(stats.top_changed){bounds=std::move(next_bounds);top->nodes=std::move(top_nodes);}
  report=stats;return true;
 }
 Result candidates(const Forest& b,int limit=100000,std::uint64_t cap=max_visits,SharedBudget* shared=nullptr)const{
  if(!top||!b.top||limit<1||limit>1000000||cap<1||cap>max_visits)return {INVALID};
  Result result{COMPLETE};result.total=static_cast<std::uint64_t>(count)*b.count;
  std::uint64_t covered=0;
  auto group_hit=[&](int i,int j,bool overlaps){
   if(!overlaps)return true;
   const auto& a=groups[i];const auto& h=b.groups[j];
   covered+=static_cast<std::uint64_t>(a.ids.size())*h.ids.size();
   auto reject=[&](const Node& l,const Node& r){result.culled+=static_cast<std::uint64_t>(l.count)*r.count;};
   auto leaf_hit=[&](int x,int y,bool ov){++result.checks;if(!ov){++result.culled;return true;}
    if(result.pairs.size()>=static_cast<std::size_t>(limit)||(shared&&!shared->pair()))return false;
    result.pairs.emplace_back(a.ids[x],h.ids[y]);return true;};
   return walk(a.tree,h.tree,a.boxes,h.boxes,result.visits,cap,reject,leaf_hit,shared);
  };
  if(!walk(*top,*b.top,bounds,b.bounds,result.visits,cap,[](const Node&,const Node&){},group_hit,shared))return {BUDGET_EXCEEDED,0,0,0,result.visits};
  if(covered>result.total||result.culled+result.pairs.size()!=covered)return {ACCOUNTING_ERROR};
  result.culled+=result.total-covered;
  std::sort(result.pairs.begin(),result.pairs.end());
  if(std::adjacent_find(result.pairs.begin(),result.pairs.end())!=result.pairs.end()||result.culled+result.pairs.size()!=result.total)return {ACCOUNTING_ERROR};
  return result;
 }
};
}
