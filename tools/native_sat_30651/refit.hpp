#pragma once
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>
#include <utility>

// Only stable-ID topology is reused. All bounds are recomputed transactionally.
// Node requires box[6], count, left/right (-1 for a leaf), and ids.
template<class Node, class Box>
bool refit_tree(const std::vector<Node>& topology, const std::vector<Box>& boxes,
                int leaf_size, std::vector<Node>& output) {
    if (boxes.empty() || boxes.size()>100000 || leaf_size<1 || leaf_size>32 ||
        topology.empty() || topology.size()>2*boxes.size()-1) return false;
    for (const auto& b:boxes)
        for (int i=0;i<3;++i)
            if (!std::isfinite(b[i]) || !std::isfinite(b[i+3]) || b[i]>b[i+3]) return false;
    auto next=topology;
    std::vector<unsigned char> seen_nodes(next.size(),0),seen_ids(boxes.size(),0);
    auto merge=[](const Box& a,const Box& b) {
        Box r{};
        for(int i=0;i<3;++i){r[i]=std::min(a[i],b[i]);r[i+3]=std::max(a[i+3],b[i+3]);}
        return r;
    };
    auto visit=[&](auto&& self,int id,int depth)->bool {
        if(depth>32 || id<0 || static_cast<std::size_t>(id)>=next.size() || seen_nodes[id]) return false;
        seen_nodes[id]=1;
        auto& n=next[id];
        if(n.count<=0 || static_cast<std::size_t>(n.count)>boxes.size()) return false;
        if(n.left==-1 && n.right==-1){
            if(n.ids.empty() || n.ids.size()>static_cast<std::size_t>(leaf_size) || n.ids.size()!=static_cast<std::size_t>(n.count))return false;
            bool first=true;
            for(int tri:n.ids){
                if(tri<0 || static_cast<std::size_t>(tri)>=boxes.size() || seen_ids[tri])return false;
                seen_ids[tri]=1;
                n.box=first?boxes[tri]:merge(n.box,boxes[tri]);first=false;
            }
            return true;
        }
        if(!n.ids.empty() || n.left<0 || n.right<0 || !self(self,n.left,depth+1) || !self(self,n.right,depth+1)) return false;
        const auto& l=next[n.left];const auto& r=next[n.right];
        if(n.count!=l.count+r.count)return false;
        n.box=merge(l.box,r.box);
        return true;
    };
    if(!visit(visit,0,0) || static_cast<std::size_t>(next[0].count)!=boxes.size() ||
       std::find(seen_nodes.begin(),seen_nodes.end(),0)!=seen_nodes.end() ||
       std::find(seen_ids.begin(),seen_ids.end(),0)!=seen_ids.end()) return false;
    output=std::move(next);
    return true;
}
