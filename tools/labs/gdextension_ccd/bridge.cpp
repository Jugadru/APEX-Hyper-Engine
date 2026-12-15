// GDE-01: binary64, bounded, read-only CCD batch bridge. No game authority.
// Input row: 18 triangle coordinates, 15 motion values (o,v,acc,wa,wb),
// duration, begin. Output row: status, lower time, upper time, witness, nodes.
// Units and status semantics are identical to the existing C++ sweep.
#define APEX_BVH_NO_MAIN
#include "../../native_sat_30651/bvh.cpp"
#include "../../native_sat_30651/multilevel.hpp"
#include "affine_bounds.hpp"
#include <map>
#define APEX_CCD_USE_EXISTING_KERNEL
#define APEX_CCD_NO_MAIN
namespace bridge_ccd {
#include "../../native_sat_30651/ccd.cpp"
}
static_assert(sizeof(double)==8 && std::numeric_limits<double>::is_iec559,
              "binary64 required");
constexpr int input_stride=35,output_stride=5,max_rows=4096;
static T decode_triangle(const double* a) {
    T t{};int k=0;
    for(V& v:t)for(double& x:v)x=a[k++];
    return t;
}
static bridge_ccd::Hit solve_motion(const T& a,const T& b,const double* m) {
    bridge_ccd::SweepRow q{};q.motion.a=a;q.motion.b=b;int k=0;
    for(V* v:{&q.motion.o,&q.motion.v,&q.motion.acc,&q.motion.wa,&q.motion.wb})
        for(double& x:*v)x=m[k++];
    q.duration=m[k++];q.begin=m[k++];
    return bridge_ccd::sweep(q);
}
static bridge_ccd::Hit solve(const double* a) {
    return solve_motion(decode_triangle(a),decode_triangle(a+9),a+18);
}
static void encode(const bridge_ccd::Hit& h,double* d) {
    d[0]=static_cast<int>(h.status);d[1]=h.lo;d[2]=h.hi;d[3]=h.witness;d[4]=h.nodes;
}
#ifdef APEX_BRIDGE_STANDALONE
int main(int argc,char** argv) {
    if(argc!=3)return 2;
    std::uint16_t endian=1;if(*reinterpret_cast<unsigned char*>(&endian)!=1)return 2;
    std::ifstream in(argv[1],std::ios::binary);
    std::ofstream out(argv[2],std::ios::binary);
    if(!in||!out)return 2;
    std::array<double,input_stride> a{};
    std::array<double,output_stride> d{};
    int n=0;
    while(in.read(reinterpret_cast<char*>(a.data()),sizeof(a))) {
        if(++n>max_rows)return 2;
        encode(solve(a.data()),d.data());
        out.write(reinterpret_cast<const char*>(d.data()),sizeof(d));
    }
    return in.eof()&&in.gcount()==0&&n>0&&out?0:2;
}
#else
#if defined(APEX_TRACY_PROFILE)
#include <tracy/Tracy.hpp>
#define APEX_PROFILE_ZONE(name) ZoneScopedN(name)
#else
#define APEX_PROFILE_ZONE(name) ((void)0)
#endif
#include <future>
#include <thread>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
using namespace godot;
// GEO-01: per-instance immutable snapshot, explicit generation, original
// coordinates and ordinal triangle identities. No deduplication or LOD.
// GEO-02: persistent component BLAS/TLAS over original triangle ordinals.
constexpr int indexed_stride=19,max_triangles=65536;
// Each component has its own translation, velocity, acceleration, angular
// velocity, and duration (13 doubles). The bounds are the existing native
// swept AABBs; candidates are not contact witnesses. All ordinals are global
// to the geometry snapshot, including the second side.
namespace bridge_forest {
using apex_multi::Forest;
constexpr int motion_stride=13,header_size=9,max_groups=4096;
using Motion=std::array<double,motion_stride>;
struct Component {
    size_t offset=0,count=0,local=0;
    double radius=0;
    Motion previous{};
};
struct Side {
    std::vector<Component> components;
    std::optional<Forest> forest;
    std::vector<Box> bounds;
    size_t count=0;
};
struct PairState {
    Side a,b;
    std::array<int64_t,4> stats{};
    bool has_stats=false;
};
struct Change {size_t component;Motion motion;std::vector<Box> bounds;};
struct Stage {std::vector<Change> changes;int64_t computed=0,reused=0;};
static bool build_side(const std::vector<T>& geometry,size_t& offset,
                       const PackedFloat64Array& counts,Side& side) {
    if(counts.size()<1||counts.size()>max_groups)return false;
    std::vector<int> ids;V zero{0,0,0};
    for(int64_t g=0;g<counts.size();++g) {
        double n=counts[g];
        if(!std::isfinite(n)||n<1||n>static_cast<double>(geometry.size()-offset)||std::floor(n)!=n)return false;
        size_t size=static_cast<size_t>(n);
        Component part;part.offset=offset;part.count=size;part.local=side.count;
        for(size_t i=0;i<size;++i)part.radius=std::max(part.radius,radius_t(geometry[offset+i]));
        if(!std::isfinite(part.radius)||part.radius>10000)return false;
        auto bounds=swept_range(geometry.data()+offset,size,zero,zero,zero,zero,0);
        side.bounds.insert(side.bounds.end(),bounds.begin(),bounds.end());
        ids.insert(ids.end(),size,static_cast<int>(g));
        offset+=size;side.count+=size;side.components.push_back(part);
    }
    side.forest=Forest::build(side.bounds,ids,static_cast<int>(counts.size()));
    return side.forest.has_value();
}
// Stage changed components only, without touching either persistent side.
// Exact binary64 equality (including numeric equivalence of signed zero)
// is the cache key, not an approximate pose comparison.
static bool stage_bounds(const std::vector<T>& geometry,const Side& side,
                         const PackedFloat64Array& motion,Stage& stage) {
    if(motion.size()!=static_cast<int64_t>(side.components.size())*motion_stride)return false;
    const double* data=motion.ptr();
    for(size_t g=0;g<side.components.size();++g) {
        const auto& part=side.components[g];const double* d=data+g*motion_stride;
        Motion key{};std::copy_n(d,motion_stride,key.begin());
        if(key==part.previous){stage.reused+=part.count;continue;}
        V o{d[0],d[1],d[2]},v{d[3],d[4],d[5]},acc{d[6],d[7],d[8]},w{d[9],d[10],d[11]};
        double duration=d[12],radius=part.radius;
        if(!finite_v(o)||!finite_v(v)||!finite_v(acc)||!finite_v(w)||!std::isfinite(duration)||duration<0||duration>2)return false;
        double rate=norm(w),speed=std::max(norm(v),norm(add(v,mul(acc,duration))))+rate*radius;
        double scale=radius+norm(o)+speed*duration;
        if(!std::isfinite(scale)||scale>10000||rate*duration>10000)return false;
        auto b=swept_range(geometry.data()+part.offset,part.count,o,v,acc,w,duration);
        for(const Box& x:b)for(int i=0;i<3;++i)
            if(!std::isfinite(x[i])||!std::isfinite(x[i+3])||x[i]>x[i+3]||std::abs(x[i])>20000||std::abs(x[i+3])>20000)return false;
        stage.computed+=part.count;
        stage.changes.push_back(Change{g,key,std::move(b)});
    }
    return true;
}
static bool publish(Side& side,const Stage& stage,Forest::Update& report) {
    if(stage.changes.empty()){
        report={0,side.components.size(),false};return true;
    }
    for(const auto& change:stage.changes){
        const auto& part=side.components[change.component];
        std::copy(change.bounds.begin(),change.bounds.end(),side.bounds.begin()+part.local);
    }
    if(!side.forest->update(side.bounds,report))return false;
    for(const auto& change:stage.changes)side.components[change.component].previous=change.motion;
    return true;
}
}
// GEO-05B3B: independent persistent mixed forest. Coordinate frames and
// motion types are fixed for the lifetime of a configuration.
namespace bridge_mixed {
using apex_multi::Forest;
using Key=std::array<double,26>;
struct Part {size_t offset,count,local;Key key;};
struct Side {std::vector<Part> parts;std::vector<Box> boxes;std::optional<Forest> forest;};
struct State {Side a,b;std::array<int64_t,4> stats{};bool shared_base=false;};
struct Change {size_t index;Key key;std::vector<Box> boxes;};
struct Stage {std::vector<Change> changes;int64_t computed=0,reused=0;};
static bool valid_key(const Key& k){
    int used=k[0]==1?14:k[0]==2?23:k[0]==3?25:0;
    if(!used)return false;
    for(int i=1;i<26;++i)if(!std::isfinite(k[i])||(i>used&&k[i]!=0))return false;
    return true;
}
static bool evaluate(const std::vector<T>& geometry,size_t offset,size_t n,const Key& k,std::vector<Box>& boxes){
    if(!valid_key(k))return false;
    boxes.reserve(n);
    for(size_t i=0;i<n;++i){
        Box box{};const T& t=geometry[offset+i];
        bool ok=k[0]==1?apex_affine::wheel_bounds(t,k.data()+1,k[13],k[14],box):
                k[0]==2?apex_affine::body_bounds(t,k.data()+1,box):
                        apex_affine::linkage_bounds(t,k.data()+1,box);
        if(!ok)return false;
        boxes.push_back(box);
    }
    return true;
}
static bool build(const std::vector<T>& geometry,size_t& offset,const PackedFloat64Array& counts,
                  const PackedFloat64Array& motion,Side& side){
    if(counts.size()<1||counts.size()>4096||motion.size()!=26*counts.size())return false;
    std::vector<int> ids;const double* src=motion.ptr();
    for(int64_t g=0;g<counts.size();++g){
        double n=counts[g];
        if(!std::isfinite(n)||n<1||n>static_cast<double>(geometry.size()-offset)||std::floor(n)!=n)return false;
        Part part{offset,static_cast<size_t>(n),side.boxes.size(),{}};
        std::copy_n(src+26*g,26,part.key.begin());
        std::vector<Box> boxes;
        if(!evaluate(geometry,offset,part.count,part.key,boxes))return false;
        side.boxes.insert(side.boxes.end(),boxes.begin(),boxes.end());
        ids.insert(ids.end(),part.count,static_cast<int>(g));
        offset+=part.count;side.parts.push_back(part);
    }
    side.forest=Forest::build(side.boxes,ids,static_cast<int>(counts.size()));
    return side.forest.has_value();
}
static bool stage(const std::vector<T>& geometry,const Side& side,const PackedFloat64Array& motion,Stage& out){
    if(motion.size()!=26*static_cast<int64_t>(side.parts.size()))return false;
    const double* src=motion.ptr();
    for(size_t i=0;i<side.parts.size();++i){
        const auto& part=side.parts[i];Key key{};std::copy_n(src+26*i,26,key.begin());
        if(!valid_key(key)||key[0]!=part.key[0])return false;
        if(key==part.key){out.reused+=part.count;continue;}
        Change c{i,key,{}};
        if(!evaluate(geometry,part.offset,part.count,key,c.boxes))return false;
        out.computed+=part.count;out.changes.push_back(std::move(c));
    }
    return true;
}
static bool publish(Side& side,const Stage& staged){
    if(staged.changes.empty())return true;
    for(const auto& c:staged.changes){
        const auto& p=side.parts[c.index];
        std::copy(c.boxes.begin(),c.boxes.end(),side.boxes.begin()+p.local);
    }
    Forest::Update report;
    if(!side.forest->update(side.boxes,report))return false;
    for(const auto& c:staged.changes)side.parts[c.index].key=c.key;
    return true;
}
}
// GEO-06B: persistent world forests; the local mixed state is authoritative.
// No reuse across a local configuration/change. Serial instance access only.
namespace bridge_world {
using apex_multi::Forest;
using Key=std::array<double,11>;
struct Side {Key key{};std::vector<Box> boxes;std::optional<Forest> forest;};
struct State {Side a,b;std::array<int64_t,4> stats{};};
struct Stage {Key key{};std::vector<Box> boxes;bool changed=false;};
static bool transform(const bridge_mixed::Side& local,const apex_affine::GlobalMotion& m,std::vector<Box>& boxes){
    boxes.reserve(local.boxes.size());
    for(const auto& x:local.boxes){
        Box world{};
        if(!apex_affine::global_box(x,m,world))return false;
        boxes.push_back(world);
    }
    return true;
}
static bool build(const bridge_mixed::Side& local,const PackedFloat64Array& motion,Side& out){
    if(motion.size()!=11)return false;
    apex_affine::GlobalMotion m{};
    if(!apex_affine::global_motion(motion.ptr(),m))return false;
    std::copy_n(motion.ptr(),11,out.key.begin());
    if(!transform(local,m,out.boxes))return false;
    std::vector<int> ids;ids.reserve(local.boxes.size());
    for(size_t i=0;i<local.parts.size();++i)ids.insert(ids.end(),local.parts[i].count,static_cast<int>(i));
    out.forest=Forest::build(out.boxes,ids,static_cast<int>(local.parts.size()));
    return out.forest.has_value();
}
static bool stage(const bridge_mixed::Side& local,const Side& side,const PackedFloat64Array& motion,Stage& out){
    if(motion.size()!=11)return false;
    apex_affine::GlobalMotion m{};
    if(!apex_affine::global_motion(motion.ptr(),m))return false;
    std::copy_n(motion.ptr(),11,out.key.begin());
    out.changed=out.key!=side.key;
    return !out.changed||transform(local,m,out.boxes);
}
static bool publish(Side& side,Stage& s){
    if(!s.changed)return true;
    Forest::Update report;
    if(!side.forest->update(s.boxes,report))return false;
    side.boxes=std::move(s.boxes);side.key=s.key;return true;
}
}
// GEO-07B: bounded fleet of independent local/world states over one
// immutable triangle snapshot. Pairwise queries only, no fleet TLAS yet.
namespace bridge_fleet {
constexpr int max_instances=24;
struct Instance {
    bridge_mixed::Side local;
    bridge_world::Side world;
    std::array<int64_t,3> stats{};
};
struct State {std::vector<Instance> instances;std::vector<Box> roots;std::optional<Tree> top;};
static Box root(const bridge_world::Side& world){
    Box r=world.boxes.front();
    for(const auto& box:world.boxes)r=unite(r,box);
    return r;
}
static bool refit_root(State& state,size_t i){
    Box box=root(state.instances[i].world);
    if(box==state.roots[i])return true;
    auto roots=state.roots;roots[i]=box;
    std::vector<Node> nodes;
    if(!refit_tree(state.top->nodes,roots,1,nodes))return false;
    state.roots=std::move(roots);state.top->nodes=std::move(nodes);return true;
}
// Traverse the vehicle TLAS once per source root, with canonical j>i.
// Leaf size one preserves stable vehicle IDs. Budget is shared across
// traversal and all descendant triangle searches.
static Result root_pairs(const State& s,uint64_t cap){
        APEX_PROFILE_ZONE("APEX/TLAS");
    Result r{COMPLETE};
    if(!s.top||cap<1||cap>max_visits)return {INVALID};
    const size_t n=s.roots.size();r.total=n*(n-1)/2;
    for(size_t i=0;i<n;++i){
        std::vector<int> stack{0};
        while(!stack.empty()){
            if(r.visits>=cap)return {BUDGET_EXCEEDED,0,0,0,r.visits};
            int id=stack.back();stack.pop_back();++r.visits;
            const auto& node=s.top->nodes[id];
            if(!overlap(s.roots[i],node.box))continue;
            if(node.left<0){
                for(int j:node.ids)if(j>static_cast<int>(i)){
                    ++r.checks;if(overlap(s.roots[i],s.roots[j]))r.pairs.emplace_back(static_cast<int>(i),j);
                }
            }else{stack.push_back(node.right);stack.push_back(node.left);}
        }
    }
    std::sort(r.pairs.begin(),r.pairs.end());
    if(r.pairs.size()>r.total||std::adjacent_find(r.pairs.begin(),r.pairs.end())!=r.pairs.end())return {ACCOUNTING_ERROR};
    r.culled=r.total-r.pairs.size();return r;
}
// GEO-09A: shared computation for full-array and persistent buffer paths.
// Retain output vector capacity across calls; never publish partial results.
// Timings are diagnostic wall-clock counters, not a Tracy profile.
struct GridProfile {int64_t root_us=0,search_us=0,append_us=0,sort_us=0;};
using Clock=std::chrono::steady_clock;
static int64_t elapsed_us(Clock::time_point t){
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now()-t).count();
}
static void grid_search(const State& s,uint64_t n,int limit,uint64_t cap,Result& out,GridProfile* profile=nullptr){
        APEX_PROFILE_ZONE("APEX/GridSearch");
    out.status=COMPLETE;out.total=out.culled=out.checks=out.visits=0;out.pairs.clear();
    if(profile)*profile={};
    auto fail=[&](Code status,uint64_t visits=0){
        out.status=status;out.total=out.culled=out.checks=0;out.visits=visits;out.pairs.clear();
    };
    auto t=Clock::now();const auto roots=root_pairs(s,cap);
    if(profile)profile->root_us=elapsed_us(t);
    if(roots.status!=COMPLETE){fail(roots.status,roots.visits);return;}
    out.visits=roots.visits;out.total=roots.total*n*n;out.culled=roots.culled*n*n;
    for(const auto& p:roots.pairs){
        if(out.visits>=cap){fail(BUDGET_EXCEEDED,out.visits);return;}
        const auto& a=s.instances[p.first].world;const auto& b=s.instances[p.second].world;
        const int remaining=limit-static_cast<int>(out.pairs.size());
        t=Clock::now();
        Result r{INVALID};
        {
            APEX_PROFILE_ZONE("APEX/DescendantSearch");
            r=a.forest->candidates(*b.forest,std::max(1,remaining),cap-out.visits);
        }
        if(profile)profile->search_us+=elapsed_us(t);
        out.visits+=r.visits;
        if(r.status!=COMPLETE){fail(r.status,out.visits);return;}
        if(r.pairs.size()>static_cast<size_t>(remaining)){fail(BUDGET_EXCEEDED,out.visits);return;}
        if(r.total!=n*n||r.culled+r.pairs.size()!=r.total){fail(ACCOUNTING_ERROR);return;}
        out.culled+=r.culled;out.checks+=r.checks;
        t=Clock::now();
        {
            APEX_PROFILE_ZONE("APEX/Append");
            for(const auto& q:r.pairs)out.pairs.emplace_back(static_cast<int>(p.first*n+q.first),static_cast<int>(p.second*n+q.second));
        }
        if(profile)profile->append_us+=elapsed_us(t);
    }
    t=Clock::now();
    {
        APEX_PROFILE_ZONE("APEX/SortAccounting");
        std::sort(out.pairs.begin(),out.pairs.end());
        if(out.culled+out.pairs.size()!=out.total||std::adjacent_find(out.pairs.begin(),out.pairs.end())!=out.pairs.end())fail(ACCOUNTING_ERROR);
    }
    if(profile)profile->sort_us=elapsed_us(t);
}
// PERF-02A: read-only parallel pair searches. Atomics enforce the actual
// shared visit and candidate reservation caps, not merely output limits.
// Successful results have identical scalar accounting and ordered IDs.
// Failure returns a canonical empty header (visit field zero means not
// reported on failure), independent of scheduling. No implicit retry.
static Result grid_parallel_search(const State& s,uint64_t n,int limit,uint64_t cap,int workers){
    if(workers==1){Result out{INVALID};grid_search(s,n,limit,cap,out);if(out.status!=COMPLETE)return {out.status};return out;}
    const auto roots=root_pairs(s,cap);
    if(roots.status!=COMPLETE)return {roots.status};
    Result out{COMPLETE};out.visits=roots.visits;out.total=roots.total*n*n;out.culled=roots.culled*n*n;
    if(roots.pairs.empty())return out;
    if(roots.visits>=cap)return {BUDGET_EXCEEDED};
    apex_multi::SharedBudget budget(cap-roots.visits,static_cast<uint64_t>(limit));
    std::vector<Result> results(roots.pairs.size(),Result{INVALID});
    std::atomic<size_t> cursor{0};
    auto worker=[&](){
        if(std::fesetround(FE_TONEAREST)!=0){budget.stopped.store(true);return false;}
        while(!budget.stopped.load(std::memory_order_relaxed)){
            const size_t i=cursor.fetch_add(1,std::memory_order_relaxed);
            if(i>=roots.pairs.size())return true;
            const auto& p=roots.pairs[i];
            const auto& a=s.instances[p.first].world;const auto& b=s.instances[p.second].world;
            results[i]=a.forest->candidates(*b.forest,limit,cap-roots.visits,&budget);
            if(results[i].status!=COMPLETE){budget.stopped.store(true);return true;}
        }
        return true;
    };
    // Futures are destroyed/joined before the borrowed state is released,
    // including exceptions from launch or worker allocation.
    try {
        std::vector<std::future<bool>> jobs; jobs.reserve(workers);
        for(int i=0;i<workers;++i)jobs.emplace_back(std::async(std::launch::async,worker));
        bool ok=true;
        for(auto& job:jobs)if(!job.get())ok=false;
        if(!ok)return {INVALID};
    }catch(...){return {INVALID};}
    for(const auto& r:results)if(r.status==ACCOUNTING_ERROR)return {ACCOUNTING_ERROR};
    if(budget.stopped.load())return {BUDGET_EXCEEDED};
    out.pairs.reserve(static_cast<size_t>(budget.pairs.load()));
    for(size_t i=0;i<results.size();++i){
        const auto& r=results[i];const auto& p=roots.pairs[i];
        if(r.status!=COMPLETE||r.total!=n*n||r.culled+r.pairs.size()!=r.total)return {ACCOUNTING_ERROR};
        out.visits+=r.visits;out.culled+=r.culled;out.checks+=r.checks;
        for(const auto& q:r.pairs)out.pairs.emplace_back(static_cast<int>(p.first*n+q.first),static_cast<int>(p.second*n+q.second));
    }
    std::sort(out.pairs.begin(),out.pairs.end());
    if(out.visits!=roots.visits+budget.visits.load()||out.visits>cap||
       out.pairs.size()!=budget.pairs.load()||out.pairs.size()>static_cast<size_t>(limit)||
       out.culled+out.pairs.size()!=out.total||std::adjacent_find(out.pairs.begin(),out.pairs.end())!=out.pairs.end())
        return {ACCOUNTING_ERROR};
    return out;
}
static PackedFloat64Array encode_result(const Result& r){
        APEX_PROFILE_ZONE("APEX/EncodeFull");
    PackedFloat64Array out;if(out.resize(6+2*r.pairs.size())!=OK)return {};
    double* d=out.ptrw();
    d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;d[5]=r.pairs.size();
    size_t k=6;for(const auto& p:r.pairs){d[k++]=p.first;d[k++]=p.second;}return out;
}
}
class ApexCcdBridge : public RefCounted {
    GDCLASS(ApexCcdBridge,RefCounted)
    std::vector<T> geometry;
    std::optional<bridge_forest::PairState> hierarchy;
    std::optional<bridge_mixed::State> mixed;
    std::optional<bridge_world::State> world_cache;
    std::optional<bridge_fleet::State> fleet;
    Result grid_buffer{INVALID};
    bridge_fleet::GridProfile grid_profile{};
    int64_t grid_token=0,grid_serial=0;
    void invalidate_grid_buffer(){
        grid_token=0;grid_buffer.status=INVALID;grid_buffer.total=grid_buffer.culled=grid_buffer.checks=grid_buffer.visits=0;
        grid_buffer.pairs.clear();grid_profile={};
    }

    int64_t generation=0;
    bool can_advance() const {return generation<std::numeric_limits<int64_t>::max();}
    bool valid_index(double x) const {
        return std::isfinite(x)&&x>=0&&x<static_cast<double>(geometry.size())&&std::floor(x)==x;
    }
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("sweep_batch","rows"),&ApexCcdBridge::sweep_batch);
        ClassDB::bind_method(D_METHOD("binary64_roundtrip","values"),&ApexCcdBridge::binary64_roundtrip);
        ClassDB::bind_method(D_METHOD("contract_version"),&ApexCcdBridge::contract_version);
        ClassDB::bind_method(D_METHOD("geometry_contract_version"),&ApexCcdBridge::geometry_contract_version);
        ClassDB::bind_method(D_METHOD("upload_geometry","triangles"),&ApexCcdBridge::upload_geometry);
        ClassDB::bind_method(D_METHOD("clear_geometry","epoch"),&ApexCcdBridge::clear_geometry);
        ClassDB::bind_method(D_METHOD("geometry_count","epoch"),&ApexCcdBridge::geometry_count);
        ClassDB::bind_method(D_METHOD("sweep_indexed","epoch","rows"),&ApexCcdBridge::sweep_indexed);
        ClassDB::bind_method(D_METHOD("forest_contract_version"),&ApexCcdBridge::forest_contract_version);
        ClassDB::bind_method(D_METHOD("affine_contract_version"),&ApexCcdBridge::affine_contract_version);
        ClassDB::bind_method(D_METHOD("affine_bounds_indexed","epoch","rows"),&ApexCcdBridge::affine_bounds_indexed);
        ClassDB::bind_method(D_METHOD("quadratic_affine_contract_version"),&ApexCcdBridge::quadratic_affine_contract_version);
        ClassDB::bind_method(D_METHOD("wheel_roll_contract_version"),&ApexCcdBridge::wheel_roll_contract_version);
        ClassDB::bind_method(D_METHOD("body_motion_contract_version"),&ApexCcdBridge::body_motion_contract_version);
        ClassDB::bind_method(D_METHOD("linkage_motion_contract_version"),&ApexCcdBridge::linkage_motion_contract_version);
        ClassDB::bind_method(D_METHOD("mixed_motion_contract_version"),&ApexCcdBridge::mixed_motion_contract_version);
        ClassDB::bind_method(D_METHOD("mixed_cache_contract_version"),&ApexCcdBridge::mixed_cache_contract_version);
        ClassDB::bind_method(D_METHOD("shared_mixed_contract_version"),&ApexCcdBridge::shared_mixed_contract_version);
        ClassDB::bind_method(D_METHOD("fleet_contract_version"),&ApexCcdBridge::fleet_contract_version);
        ClassDB::bind_method(D_METHOD("grid_contract_version"),&ApexCcdBridge::grid_contract_version);
        ClassDB::bind_method(D_METHOD("parallel_grid_contract_version"),&ApexCcdBridge::parallel_grid_contract_version);
        ClassDB::bind_method(D_METHOD("grid_parallel_candidates","epoch","workers","pair_limit","visit_limit"),&ApexCcdBridge::grid_parallel_candidates);
        ClassDB::bind_method(D_METHOD("grid_buffer_contract_version"),&ApexCcdBridge::grid_buffer_contract_version);
        ClassDB::bind_method(D_METHOD("tracy_connected"),&ApexCcdBridge::tracy_connected);
        ClassDB::bind_method(D_METHOD("grid_buffer_begin","epoch","pair_limit","visit_limit"),&ApexCcdBridge::grid_buffer_begin);
        ClassDB::bind_method(D_METHOD("grid_buffer_page","epoch","token","offset","count"),&ApexCcdBridge::grid_buffer_page);
        ClassDB::bind_method(D_METHOD("grid_buffer_profile","epoch","token"),&ApexCcdBridge::grid_buffer_profile);
        ClassDB::bind_method(D_METHOD("grid_buffer_release","epoch","token"),&ApexCcdBridge::grid_buffer_release);
        ClassDB::bind_method(D_METHOD("grid_vehicle_pairs","epoch","visit_limit"),&ApexCcdBridge::grid_vehicle_pairs);
        ClassDB::bind_method(D_METHOD("grid_triangle_candidates","epoch","pair_limit","visit_limit"),&ApexCcdBridge::grid_triangle_candidates);
        ClassDB::bind_method(D_METHOD("configure_fleet","epoch","counts","instances","local_rows","world_rows"),&ApexCcdBridge::configure_fleet);
        ClassDB::bind_method(D_METHOD("fleet_storage","epoch"),&ApexCcdBridge::fleet_storage);
        ClassDB::bind_method(D_METHOD("fleet_instance_stats","epoch","instance"),&ApexCcdBridge::fleet_instance_stats);
        ClassDB::bind_method(D_METHOD("update_fleet_instance","epoch","instance","local_rows","world_row"),&ApexCcdBridge::update_fleet_instance);
        ClassDB::bind_method(D_METHOD("fleet_pair_candidates","epoch","a","b","pair_limit","visit_limit"),&ApexCcdBridge::fleet_pair_candidates);
        ClassDB::bind_method(D_METHOD("configure_shared_mixed_cache","epoch","counts","motion_a","motion_b"),&ApexCcdBridge::configure_shared_mixed_cache);
        ClassDB::bind_method(D_METHOD("mixed_geometry_storage","epoch"),&ApexCcdBridge::mixed_geometry_storage);
        ClassDB::bind_method(D_METHOD("global_mixed_contract_version"),&ApexCcdBridge::global_mixed_contract_version);
        ClassDB::bind_method(D_METHOD("world_cache_contract_version"),&ApexCcdBridge::world_cache_contract_version);
        ClassDB::bind_method(D_METHOD("configure_world_cache","epoch","motion_a","motion_b"),&ApexCcdBridge::configure_world_cache);
        ClassDB::bind_method(D_METHOD("world_cache_stats","epoch"),&ApexCcdBridge::world_cache_stats);
        ClassDB::bind_method(D_METHOD("world_cached_candidates","epoch","motion_a","motion_b","pair_limit","visit_limit"),&ApexCcdBridge::world_cached_candidates);
        ClassDB::bind_method(D_METHOD("global_mixed_bounds","epoch","side","motion"),&ApexCcdBridge::global_mixed_bounds);
        ClassDB::bind_method(D_METHOD("global_mixed_candidates","epoch","motion_a","motion_b","pair_limit","visit_limit"),&ApexCcdBridge::global_mixed_candidates);
        ClassDB::bind_method(D_METHOD("configure_mixed_cache","epoch","counts_a","counts_b","motion_a","motion_b"),&ApexCcdBridge::configure_mixed_cache);
        ClassDB::bind_method(D_METHOD("mixed_cache_stats","epoch"),&ApexCcdBridge::mixed_cache_stats);
        ClassDB::bind_method(D_METHOD("mixed_cached_candidates","epoch","motion_a","motion_b","pair_limit","visit_limit"),&ApexCcdBridge::mixed_cached_candidates);
        ClassDB::bind_method(D_METHOD("mixed_motion_candidates","epoch","counts_a","counts_b","motion_a","motion_b","pair_limit","visit_limit"),&ApexCcdBridge::mixed_motion_candidates);
        ClassDB::bind_method(D_METHOD("linkage_motion_bounds_indexed","epoch","rows"),&ApexCcdBridge::linkage_motion_bounds_indexed);
        ClassDB::bind_method(D_METHOD("body_motion_bounds_indexed","epoch","rows"),&ApexCcdBridge::body_motion_bounds_indexed);
        ClassDB::bind_method(D_METHOD("wheel_roll_bounds_indexed","epoch","rows"),&ApexCcdBridge::wheel_roll_bounds_indexed);
        ClassDB::bind_method(D_METHOD("quadratic_affine_bounds_indexed","epoch","rows","depth"),&ApexCcdBridge::quadratic_affine_bounds_indexed);
        ClassDB::bind_method(D_METHOD("forest_cache_stats","epoch"),&ApexCcdBridge::forest_cache_stats);
        ClassDB::bind_method(D_METHOD("configure_forest","epoch","counts_a","counts_b"),&ApexCcdBridge::configure_forest);
        ClassDB::bind_method(D_METHOD("forest_candidates","epoch","motion_a","motion_b","pair_limit","visit_limit"),&ApexCcdBridge::forest_candidates);
    }
public:
    int64_t contract_version() const {return 1;}
    int64_t geometry_contract_version() const {return 1;}
    // -1 means rejected, without mutating the existing snapshot. Finite
    // degenerate triangles are retained for the kernel's existing status.
    int64_t upload_geometry(const PackedFloat64Array& x) {
        const int64_t n=x.size();
        if(n<=0||n%9||n/9>max_triangles||!can_advance())return -1;
        const double* src=x.ptr();
        for(int64_t i=0;i<n;++i)if(!std::isfinite(src[i]))return -1;
        std::vector<T> next;next.reserve(n/9);
        for(int64_t i=0;i<n;i+=9)next.push_back(decode_triangle(src+i));
        geometry.swap(next);
        hierarchy.reset();
        mixed.reset();
        world_cache.reset();
        fleet.reset();
        invalidate_grid_buffer();
        return ++generation;
    }
    bool clear_geometry(int64_t epoch) {
        if(epoch!=generation||geometry.empty()||!can_advance())return false;
        std::vector<T>().swap(geometry);
        hierarchy.reset();
        mixed.reset();
        world_cache.reset();
        fleet.reset();
        invalidate_grid_buffer();
        ++generation;
        return true;
    }
    int64_t geometry_count(int64_t epoch) const {
        return epoch==generation&&!geometry.empty()?static_cast<int64_t>(geometry.size()):-1;
    }
    // Row: two exact integral triangle ordinals followed by 17 motion values.
    // Invalid snapshot/index rejects the entire batch; invalid motion is
    // handled by the unchanged kernel. Caller must serialize instance access.
    PackedFloat64Array sweep_indexed(int64_t epoch,const PackedFloat64Array& rows) const {
        const int64_t n=rows.size();
        if(epoch!=generation||geometry.empty()||n<=0||n%indexed_stride||n/indexed_stride>max_rows)return {};
        const double* data=rows.ptr();
        for(int64_t i=0;i<n;i+=indexed_stride)
            if(!valid_index(data[i])||!valid_index(data[i+1]))return {};
        PackedFloat64Array out;
        if(out.resize(n/indexed_stride*output_stride)!=OK)return {};
        double* dest=out.ptrw();
        for(int64_t i=0,j=0;i<n;i+=indexed_stride,j+=output_stride)
            encode(solve_motion(geometry[static_cast<size_t>(data[i])],
                                geometry[static_cast<size_t>(data[i+1])],data+i+2),dest+j);
        return out;
    }
    int64_t forest_contract_version() const {return 1;}
    int64_t affine_contract_version() const {return 1;}
    // Row: triangle ordinal + two column-major affine transforms (24 doubles).
    // Result: six conservative bounds per triangle. Empty means rejected,
    // never a certificate of separation. No mutation of rigid cache/forest.
    PackedFloat64Array affine_bounds_indexed(int64_t epoch,const PackedFloat64Array& rows) const {
        constexpr int stride=25;
        const int64_t n=rows.size();
        if(epoch!=generation||geometry.empty()||n<=0||n%stride||n/stride>max_rows)return {};
        const double* src=rows.ptr();
        PackedFloat64Array out;
        if(out.resize(n/stride*6)!=OK)return {};
        double* dst=out.ptrw();
        for(int64_t i=0,j=0;i<n;i+=stride,j+=6){
            if(!valid_index(src[i]))return {};
            Box box{};
            if(!apex_affine::bounds(geometry[static_cast<size_t>(src[i])],src+i+1,box))return {};
            std::copy(box.begin(),box.end(),dst+j);
        }
        return out;
    }
    int64_t quadratic_affine_contract_version() const {return 1;}
    // Row: ordinal and three 12-double affine control transforms.
    // Bounded subdivision depth 0..6; no live authority or TOI.
    PackedFloat64Array quadratic_affine_bounds_indexed(int64_t epoch,const PackedFloat64Array& rows,int64_t depth) const {
        constexpr int stride=37;
        const int64_t n=rows.size();
        if(epoch!=generation||geometry.empty()||n<=0||n%stride||n/stride>max_rows||depth<0||depth>6)return {};
        const double* src=rows.ptr();
        PackedFloat64Array out;
        if(out.resize(n/stride*6)!=OK)return {};
        double* dst=out.ptrw();
        for(int64_t i=0,j=0;i<n;i+=stride,j+=6){
            if(!valid_index(src[i]))return {};
            Box box{};
            if(!apex_affine::quadratic_bounds(geometry[static_cast<size_t>(src[i])],src+i+1,static_cast<int>(depth),box))return {};
            std::copy(box.begin(),box.end(),dst+j);
        }
        return out;
    }
    int64_t wheel_roll_contract_version() const {return 1;}
    // Row: spin-local triangle ordinal, fixed affine mount (12 doubles),
    // ordered angular interval within [-1,1] rad. Read-only; no TOI.
    PackedFloat64Array wheel_roll_bounds_indexed(int64_t epoch,const PackedFloat64Array& rows) const {
        constexpr int stride=15;
        const int64_t n=rows.size();
        if(epoch!=generation||geometry.empty()||n<=0||n%stride||n/stride>max_rows)return {};
        const double* src=rows.ptr();
        PackedFloat64Array out;
        if(out.resize(n/stride*6)!=OK)return {};
        double* dst=out.ptrw();
        for(int64_t i=0,j=0;i<n;i+=stride,j+=6){
            if(!valid_index(src[i]))return {};
            Box box{};
            if(!apex_affine::wheel_bounds(geometry[static_cast<size_t>(src[i])],src+i+1,src[i+13],src[i+14],box))return {};
            std::copy(box.begin(),box.end(),dst+j);
        }
        return out;
    }
    int64_t body_motion_contract_version() const {return 1;}
    // Row: triangle ordinal, fixed root affine transform, DRS hinge,
    // ordered pitch/roll/DRS/heave ranges. Read-only; no live authority.
    PackedFloat64Array body_motion_bounds_indexed(int64_t epoch,const PackedFloat64Array& rows) const {
        constexpr int stride=24;
        const int64_t n=rows.size();
        if(epoch!=generation||geometry.empty()||n<=0||n%stride||n/stride>max_rows)return {};
        const double* src=rows.ptr();
        PackedFloat64Array out;
        if(out.resize(n/stride*6)!=OK)return {};
        double* dst=out.ptrw();
        for(int64_t i=0,j=0;i<n;i+=stride,j+=6){
            if(!valid_index(src[i]))return {};
            Box box{};
            if(!apex_affine::body_bounds(geometry[static_cast<size_t>(src[i])],src+i+1,box))return {};
            std::copy(box.begin(),box.end(),dst+j);
        }
        return out;
    }
    int64_t linkage_motion_contract_version() const {return 1;}
    // Row: ordinal, fixed root (12), inner/outer anchors (6), authored
    // height (1), ordered pitch/roll/heave ranges (6). Read-only.
    PackedFloat64Array linkage_motion_bounds_indexed(int64_t epoch,const PackedFloat64Array& rows) const {
        constexpr int stride=26;
        const int64_t n=rows.size();
        if(epoch!=generation||geometry.empty()||n<=0||n%stride||n/stride>max_rows)return {};
        const double* src=rows.ptr();
        PackedFloat64Array out;
        if(out.resize(n/stride*6)!=OK)return {};
        double* dst=out.ptrw();
        for(int64_t i=0,j=0;i<n;i+=stride,j+=6){
            if(!valid_index(src[i]))return {};
            Box box{};
            if(!apex_affine::linkage_bounds(geometry[static_cast<size_t>(src[i])],src+i+1,box))return {};
            std::copy(box.begin(),box.end(),dst+j);
        }
        return out;
    }
    int64_t mixed_motion_contract_version() const {return 1;}
    // GEO-05B3A: independent, transient mixed-motion forest. Each component
    // row is [type,25 payload doubles]; 1 wheel(14), 2 body(23), 3 link(25).
    // Unused trailing payload must be zero. Counts partition the snapshot
    // without welding/reordering. All motion rows cover a common query window
    // by caller contract; independent ranges need not be synchronized.
    // Header: status,total,culled,checks,visits,pair_count; global ordinal pairs.
    // Rejected input returns empty; budget exhaustion returns status 2 and
    // no partial pairs. No changes to the existing persistent rigid forest.
    PackedFloat64Array mixed_motion_candidates(int64_t epoch,const PackedFloat64Array& ca,
        const PackedFloat64Array& cb,const PackedFloat64Array& ma,const PackedFloat64Array& mb,
        int64_t pair_limit,int64_t visit_limit) const {
        if(epoch!=generation||geometry.empty()||pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        size_t offset=0;
        auto build=[&](const PackedFloat64Array& counts,const PackedFloat64Array& motion)->std::optional<apex_multi::Forest>{
            if(counts.size()<1||counts.size()>4096||motion.size()!=26*counts.size())return {};
            std::vector<Box> boxes;std::vector<int> ids;
            const double* src=motion.ptr();
            for(int64_t g=0;g<counts.size();++g){
                const double n=counts[g],*row=src+26*g;
                if(!std::isfinite(n)||n<1||n>static_cast<double>(geometry.size()-offset)||std::floor(n)!=n)return {};
                int used=row[0]==1?14:row[0]==2?23:row[0]==3?25:0;
                if(!used)return {};
                for(int k=used+1;k<26;++k)if(row[k]!=0)return {};
                for(size_t j=0;j<static_cast<size_t>(n);++j){
                    Box box{};const T& tri=geometry[offset+j];
                    bool ok=row[0]==1?apex_affine::wheel_bounds(tri,row+1,row[13],row[14],box):
                            row[0]==2?apex_affine::body_bounds(tri,row+1,box):
                                      apex_affine::linkage_bounds(tri,row+1,box);
                    if(!ok)return {};
                    boxes.push_back(box);ids.push_back(static_cast<int>(g));
                }
                offset+=static_cast<size_t>(n);
            }
            return apex_multi::Forest::build(boxes,ids,static_cast<int>(counts.size()));
        };
        auto a=build(ca,ma);
        if(!a)return {};
        const size_t split=offset;
        auto b=build(cb,mb);
        if(!b||offset!=geometry.size())return {};
        auto r=a->candidates(*b,static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit));
        if(r.status!=::COMPLETE&&!r.pairs.empty())return {};
        PackedFloat64Array out;
        if(out.resize(6+2*r.pairs.size())!=OK)return {};
        double* d=out.ptrw();
        d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;d[5]=r.pairs.size();
        size_t k=6;
        for(const ::Pair& p:r.pairs){d[k++]=p.first;d[k++]=split+p.second;}
        return out;
    }
    int64_t mixed_cache_contract_version() const {return 1;}
    int64_t grid_contract_version() const {return 1;}
    int64_t parallel_grid_contract_version() const {return 1;}
    // Synchronous caller; only independent pair traversal is parallel.
    // Do not mutate or access the bridge concurrently from other callers.
    // Workers=1 retains the serial fallback. No Godot API on workers.
    PackedFloat64Array grid_parallel_candidates(int64_t epoch,int64_t workers,int64_t pair_limit,int64_t visit_limit) const {
        if(epoch!=generation||!fleet||(workers!=1&&workers!=2&&workers!=4)||
           pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits||
           std::fegetround()!=FE_TONEAREST)return {};
        return bridge_fleet::encode_result(bridge_fleet::grid_parallel_search(*fleet,geometry.size(),static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit),static_cast<int>(workers)));
    }

    // Six-field header with vehicle IDs, no self pairs.
    PackedFloat64Array grid_vehicle_pairs(int64_t epoch,int64_t visit_limit) const {
        if(epoch!=generation||!fleet||visit_limit<1||visit_limit>max_visits)return {};
        return bridge_fleet::encode_result(bridge_fleet::root_pairs(*fleet,static_cast<uint64_t>(visit_limit)));
    }
    // Complete grid triangle list, canonical global IDs, one shared visit
    // and output budget across TLAS and all selected descendant forests.
    // Any failure suppresses the ENTIRE candidate list, never partial data.
    PackedFloat64Array grid_triangle_candidates(int64_t epoch,int64_t pair_limit,int64_t visit_limit) const {
        if(epoch!=generation||!fleet||pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        Result out{INVALID};
        bridge_fleet::grid_search(*fleet,geometry.size(),static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit),out);
        return bridge_fleet::encode_result(out);
    }
    int64_t grid_buffer_contract_version() const {return 1;}
    bool tracy_connected() const {
#if defined(APEX_TRACY_PROFILE)
        return TracyIsConnected;
#else
        return false;
#endif
    }

    // Header: existing six fields plus a positive opaque token on COMPLETE.
    // Valid attempts revoke the prior token, including budget exhaustion.
    // Malformed arguments leave an existing token untouched. A zero-pair
    // COMPLETE is distinguished from failure by status and positive token.
    PackedFloat64Array grid_buffer_begin(int64_t epoch,int64_t pair_limit,int64_t visit_limit){
        APEX_PROFILE_ZONE("APEX/BufferBegin");
        constexpr int64_t max_exact_token=9007199254740991LL;
        if(epoch!=generation||!fleet||pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits||
           grid_serial>=max_exact_token||std::fegetround()!=FE_TONEAREST)return {};
        invalidate_grid_buffer();
        bridge_fleet::grid_search(*fleet,geometry.size(),static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit),grid_buffer,&grid_profile);
        PackedFloat64Array out;if(out.resize(7)!=OK){invalidate_grid_buffer();return {};}
        if(grid_buffer.status==COMPLETE)grid_token=++grid_serial;
        double* d=out.ptrw();
        d[0]=static_cast<int>(grid_buffer.status);d[1]=grid_buffer.total;d[2]=grid_buffer.culled;
        d[3]=grid_buffer.checks;d[4]=grid_buffer.visits;d[5]=grid_buffer.pairs.size();d[6]=grid_token;
        return out;
    }
    // Strict page ranges in pairs, at most 4096 pairs per read.
    // No implicit truncation; invalid/stale/empty ranges return empty.
    PackedFloat64Array grid_buffer_page(int64_t epoch,int64_t token,int64_t offset,int64_t count) const {
        APEX_PROFILE_ZONE("APEX/BufferPage");
        if(epoch!=generation||!fleet||token<=0||token!=grid_token||offset<0||count<1||count>4096)return {};
        const size_t n=grid_buffer.pairs.size(),o=static_cast<size_t>(offset),k=static_cast<size_t>(count);
        if(o>n||k>n-o)return {};
        PackedFloat64Array out;if(out.resize(2*count)!=OK)return {};
        double* d=out.ptrw();
        for(size_t i=0;i<k;++i){const auto& p=grid_buffer.pairs[o+i];d[2*i]=p.first;d[2*i+1]=p.second;}
        return out;
    }
    // [root, descendant search, append, sort+accounting microseconds,
    //  native pair bytes, live payload bytes, reserved vector bytes].
    // These counters omit Godot transfer/read costs and other allocations.
    PackedFloat64Array grid_buffer_profile(int64_t epoch,int64_t token) const {
        if(epoch!=generation||!fleet||token<=0||token!=grid_token)return {};
        PackedFloat64Array out;if(out.resize(7)!=OK)return {};
        double* d=out.ptrw();
        d[0]=grid_profile.root_us;d[1]=grid_profile.search_us;d[2]=grid_profile.append_us;d[3]=grid_profile.sort_us;
        d[4]=sizeof(::Pair);d[5]=grid_buffer.pairs.size()*sizeof(::Pair);d[6]=grid_buffer.pairs.capacity()*sizeof(::Pair);
        return out;
    }
    // Explicit release revokes token and frees candidate vector capacity.
    bool grid_buffer_release(int64_t epoch,int64_t token){
        if(epoch!=generation||!fleet||token<=0||token!=grid_token)return false;
        invalidate_grid_buffer();std::vector<::Pair>().swap(grid_buffer.pairs);return true;
    }
    int64_t fleet_contract_version() const {return 1;}
    // All instances share the same partition and authored motion types.
    // Each local row block has 26*groups doubles, each world block has 11.
    // Successful configure replaces the fleet atomically. Other bridge
    // modes are independent; only geometry upload/clear invalidate all.
    bool configure_fleet(int64_t epoch,const PackedFloat64Array& counts,int64_t instances,
                         const PackedFloat64Array& local_rows,const PackedFloat64Array& world_rows){
        if(epoch!=generation||geometry.empty()||std::fegetround()!=FE_TONEAREST||
           instances<2||instances>bridge_fleet::max_instances||counts.size()<1||counts.size()>4096)return false;
        const int64_t stride=26*counts.size();
        if(local_rows.size()!=instances*stride||world_rows.size()!=instances*11)return false;
        // Validate common type identity before any expensive construction.
        for(int64_t i=1;i<instances;++i)for(int64_t g=0;g<counts.size();++g)
            if(local_rows[i*stride+26*g]!=local_rows[26*g])return false;
        bridge_fleet::State next;next.instances.reserve(instances);
        for(int64_t i=0;i<instances;++i){
            bridge_fleet::Instance v;size_t offset=0;
            auto l=local_rows.slice(i*stride,(i+1)*stride);
            auto w=world_rows.slice(i*11,(i+1)*11);
            if(!bridge_mixed::build(geometry,offset,counts,l,v.local)||offset!=geometry.size()||
               !bridge_world::build(v.local,w,v.world))return false;
            v.stats={counts.size(),static_cast<int64_t>(offset),static_cast<int64_t>(offset)};
            next.instances.push_back(std::move(v));
        }
        for(const auto& v:next.instances)next.roots.push_back(bridge_fleet::root(v.world));
        next.top.emplace(next.roots,1);
        fleet=std::move(next);invalidate_grid_buffer();return true;
    }
    // [instances, stored triangles, logical triangles, component instances,
    //  bytes per triangle, stored payload bytes, duplicated payload bytes].
    // Not total memory, allocator capacity or RSS.
    PackedFloat64Array fleet_storage(int64_t epoch) const {
        if(epoch!=generation||!fleet)return {};
        const size_t n=fleet->instances.size(),stored=geometry.size();
        PackedFloat64Array out;if(out.resize(7)!=OK)return {};
        double* d=out.ptrw();
        d[0]=n;d[1]=stored;d[2]=n*stored;d[3]=n*fleet->instances[0].local.parts.size();
        d[4]=sizeof(T);d[5]=stored*sizeof(T);d[6]=n*stored*sizeof(T);
        return out;
    }
    PackedFloat64Array fleet_instance_stats(int64_t epoch,int64_t instance) const {
        if(epoch!=generation||!fleet||instance<0||instance>=static_cast<int64_t>(fleet->instances.size()))return {};
        PackedFloat64Array out;if(out.resize(3)!=OK)return {};
        for(int i=0;i<3;++i)out.set(i,static_cast<double>(fleet->instances[instance].stats[i]));
        return out;
    }
    // Local changes stage all affected component boxes before publication.
    // For changed local state, rebuild just this instance's world forest
    // from prospective boxes; for world-only changes, refit its forest.
    // Invalid input changes nothing. Unexpected refit failure invalidates
    // the fleet rather than expose stale bounds. Caller serializes access.
    bool update_fleet_instance(int64_t epoch,int64_t instance,const PackedFloat64Array& l,const PackedFloat64Array& w){
        APEX_PROFILE_ZONE("APEX/FleetUpdate");
        if(epoch!=generation||!fleet||instance<0||instance>=static_cast<int64_t>(fleet->instances.size())||
           std::fegetround()!=FE_TONEAREST)return false;
        auto& v=fleet->instances[instance];bridge_mixed::Stage staged;
        if(!bridge_mixed::stage(geometry,v.local,l,staged))return false;
        int64_t world_work=0;
        if(!staged.changes.empty()){
            bridge_mixed::Side prospective;
            prospective.parts=v.local.parts;prospective.boxes=v.local.boxes;
            for(const auto& c:staged.changes){
                const auto& p=prospective.parts[c.index];
                std::copy(c.boxes.begin(),c.boxes.end(),prospective.boxes.begin()+p.local);
            }
            bridge_world::Side next;
            if(!bridge_world::build(prospective,w,next))return false;
            if(!bridge_mixed::publish(v.local,staged)){fleet.reset();invalidate_grid_buffer();return false;}
            world_work=static_cast<int64_t>(next.boxes.size());v.world=std::move(next);
        }else{
            bridge_world::Stage ws;
            if(!bridge_world::stage(v.local,v.world,w,ws))return false;
            if(ws.changed)world_work=static_cast<int64_t>(ws.boxes.size());
            if(!bridge_world::publish(v.world,ws)){fleet.reset();invalidate_grid_buffer();return false;}
        }
        if(world_work&&!bridge_fleet::refit_root(*fleet,static_cast<size_t>(instance))){fleet.reset();invalidate_grid_buffer();return false;}
        if(world_work||!staged.changes.empty())invalidate_grid_buffer();
        v.stats={static_cast<int64_t>(staged.changes.size()),staged.computed,world_work};
        return true;
    }
    // Canonical distinct instance order a<b, six-field header and global
    // logical ordinals instance*base_triangle_count + original_face.
    // Budget failure contains no partial candidates; no mutation.
    PackedFloat64Array fleet_pair_candidates(int64_t epoch,int64_t a,int64_t b,int64_t pair_limit,int64_t visit_limit) const {
        if(epoch!=generation||!fleet||a<0||b<=a||b>=static_cast<int64_t>(fleet->instances.size())||
           pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        const auto& x=fleet->instances[a].world;const auto& y=fleet->instances[b].world;
        auto r=x.forest->candidates(*y.forest,static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit));
        if(r.status!=::COMPLETE&&!r.pairs.empty())return {};
        PackedFloat64Array out;if(out.resize(6+2*r.pairs.size())!=OK)return {};
        double* d=out.ptrw();
        d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;d[5]=r.pairs.size();
        size_t k=6,n=geometry.size();
        for(const ::Pair& p:r.pairs){d[k++]=a*n+p.first;d[k++]=b*n+p.second;}
        return out;
    }
    int64_t shared_mixed_contract_version() const {return 1;}
    // GEO-07A: both sides reference the SAME immutable geometry snapshot.
    // Each has a separate partition state, envelopes, keys and forests.
    // The component frame/type is identical across both instances.
    // Logical candidate IDs retain the existing second-side offset.
    // Upload/clear or successful reconfiguration invalidates descendants.
    // No geometry duplication and no cross-instance mutable sharing.
    bool configure_shared_mixed_cache(int64_t epoch,const PackedFloat64Array& counts,
                                      const PackedFloat64Array& ma,const PackedFloat64Array& mb){
        if(epoch!=generation||geometry.empty()||std::fegetround()!=FE_TONEAREST||
           counts.size()<1||counts.size()>4096||
           ma.size()!=26*counts.size()||mb.size()!=ma.size())return false;
        for(int64_t i=0;i<counts.size();++i)
            if(ma[i*26]!=mb[i*26])return false;
        bridge_mixed::State next;
        size_t oa=0,ob=0;
        if(!bridge_mixed::build(geometry,oa,counts,ma,next.a)||oa!=geometry.size()||
           !bridge_mixed::build(geometry,ob,counts,mb,next.b)||ob!=geometry.size())return false;
        next.shared_base=true;
        next.stats={2*counts.size(),0,static_cast<int64_t>(oa+ob),0};
        mixed=std::move(next);world_cache.reset();return true;
    }
    // Counts/bytes for the triangle vector ONLY, not total memory or RSS.
    // [shared mode, stored triangles, logical triangles, triangle bytes,
    //  stored payload bytes, logical duplicated payload bytes].
    PackedFloat64Array mixed_geometry_storage(int64_t epoch) const {
        if(epoch!=generation||!mixed)return {};
        const size_t stored=geometry.size();
        const size_t logical=mixed->a.boxes.size()+mixed->b.boxes.size();
        PackedFloat64Array out;
        if(out.resize(6)!=OK)return {};
        double* d=out.ptrw();
        d[0]=mixed->shared_base?1:0;d[1]=stored;d[2]=logical;
        d[3]=sizeof(T);d[4]=stored*sizeof(T);d[5]=logical*sizeof(T);
        return out;
    }

    // Configuration counts as one full computation. Failed configuration
    // leaves the prior mixed state unchanged. Caller must serialize access.
    bool configure_mixed_cache(int64_t epoch,const PackedFloat64Array& ca,const PackedFloat64Array& cb,
                                const PackedFloat64Array& ma,const PackedFloat64Array& mb){
        if(epoch!=generation||geometry.empty()||std::fegetround()!=FE_TONEAREST)return false;
        bridge_mixed::State next;size_t offset=0;
        if(!bridge_mixed::build(geometry,offset,ca,ma,next.a)||
           !bridge_mixed::build(geometry,offset,cb,mb,next.b)||offset!=geometry.size())return false;
        next.stats={ca.size()+cb.size(),0,static_cast<int64_t>(offset),0};
        mixed=std::move(next);world_cache.reset();return true;
    }
    PackedFloat64Array mixed_cache_stats(int64_t epoch) const {
        if(epoch!=generation||!mixed)return {};
        PackedFloat64Array out;
        if(out.resize(4)!=OK)return {};
        for(int i=0;i<4;++i)out.set(i,static_cast<double>(mixed->stats[i]));
        return out;
    }
    // Same six-field header as transient query. On a valid budget failure
    // the new motion state remains cached; no partial candidates exposed.
    // Invalid input changes neither side. Unexpected refit failure invalidates
    // the whole mixed state. Existing rigid hierarchy is never touched.
    PackedFloat64Array mixed_cached_candidates(int64_t epoch,const PackedFloat64Array& ma,const PackedFloat64Array& mb,
                                                int64_t pair_limit,int64_t visit_limit){
        if(epoch!=generation||!mixed||std::fegetround()!=FE_TONEAREST||
           pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        auto& h=*mixed;bridge_mixed::Stage a,b;
        if(!bridge_mixed::stage(geometry,h.a,ma,a)||!bridge_mixed::stage(geometry,h.b,mb,b))return {};
        // Both sides are staged successfully. Any changed local key
        // invalidates world data even when the query budget is exhausted.
        if(!a.changes.empty()||!b.changes.empty())world_cache.reset();
        if(!bridge_mixed::publish(h.a,a)||!bridge_mixed::publish(h.b,b)){mixed.reset();world_cache.reset();return {};}
        h.stats={static_cast<int64_t>(a.changes.size()+b.changes.size()),
                 static_cast<int64_t>(h.a.parts.size()+h.b.parts.size()-a.changes.size()-b.changes.size()),
                 a.computed+b.computed,a.reused+b.reused};
        auto r=h.a.forest->candidates(*h.b.forest,static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit));
        if(r.status!=::COMPLETE&&!r.pairs.empty()){mixed.reset();world_cache.reset();return {};}
        PackedFloat64Array out;
        if(out.resize(6+2*r.pairs.size())!=OK)return {};
        double* d=out.ptrw();
        d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;d[5]=r.pairs.size();
        size_t k=6;
        for(const ::Pair& p:r.pairs){d[k++]=p.first;d[k++]=h.a.boxes.size()+p.second;}
        return out;
    }
    int64_t global_mixed_contract_version() const {return 1;}
    // Local boxes must already be configured in vehicle-local coordinates.
    // Global row: ordered yaw endpoints, three quadratic translation controls
    // (xyz each). Caller supplies common time window and local provenance.
    // Global queries never modify or re-evaluate local motion/cache.
    PackedFloat64Array global_mixed_bounds(int64_t epoch,int64_t side,const PackedFloat64Array& motion) const {
        if(epoch!=generation||!mixed||(side!=0&&side!=1)||motion.size()!=11)return {};
        apex_affine::GlobalMotion m{};
        if(!apex_affine::global_motion(motion.ptr(),m))return {};
        const auto& h=side==0?mixed->a:mixed->b;
        PackedFloat64Array out;
        if(out.resize(6*h.boxes.size())!=OK)return {};
        double* dst=out.ptrw();
        for(const auto& local:h.boxes){
            Box world{};
            if(!apex_affine::global_box(local,m,world))return {};
            dst=std::copy(world.begin(),world.end(),dst);
        }
        return out;
    }
    // World forest is transient. Output uses existing six-field header.
    // Budget exhaustion never represents separation. No cache publication.
    PackedFloat64Array global_mixed_candidates(int64_t epoch,const PackedFloat64Array& ma,const PackedFloat64Array& mb,
                                                int64_t pair_limit,int64_t visit_limit) const {
        if(epoch!=generation||!mixed||ma.size()!=11||mb.size()!=11||
           pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        auto build=[](const bridge_mixed::Side& side,const PackedFloat64Array& motion)->std::optional<apex_multi::Forest>{
            apex_affine::GlobalMotion m{};
            if(!apex_affine::global_motion(motion.ptr(),m))return {};
            std::vector<Box> boxes;boxes.reserve(side.boxes.size());
            std::vector<int> ids;ids.reserve(side.boxes.size());
            for(const auto& local:side.boxes){
                Box world{};
                if(!apex_affine::global_box(local,m,world))return {};
                boxes.push_back(world);
            }
            for(size_t i=0;i<side.parts.size();++i)ids.insert(ids.end(),side.parts[i].count,static_cast<int>(i));
            return apex_multi::Forest::build(boxes,ids,static_cast<int>(side.parts.size()));
        };
        auto a=build(mixed->a,ma);if(!a)return {};
        auto b=build(mixed->b,mb);if(!b)return {};
        auto r=a->candidates(*b,static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit));
        if(r.status!=::COMPLETE&&!r.pairs.empty())return {};
        PackedFloat64Array out;
        if(out.resize(6+2*r.pairs.size())!=OK)return {};
        double* d=out.ptrw();
        d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;d[5]=r.pairs.size();
        size_t k=6;
        for(const ::Pair& p:r.pairs){d[k++]=p.first;d[k++]=mixed->a.boxes.size()+p.second;}
        return out;
    }
    int64_t world_cache_contract_version() const {return 1;}
    // Stats: transformed sides, reused sides, transformed triangles,
    // reused triangles. Local mixed cache remains unchanged.
    bool configure_world_cache(int64_t epoch,const PackedFloat64Array& a,const PackedFloat64Array& b){
        if(epoch!=generation||!mixed)return false;
        bridge_world::State next;
        if(!bridge_world::build(mixed->a,a,next.a)||!bridge_world::build(mixed->b,b,next.b))return false;
        next.stats={2,0,static_cast<int64_t>(next.a.boxes.size()+next.b.boxes.size()),0};
        world_cache=std::move(next);return true;
    }
    PackedFloat64Array world_cache_stats(int64_t epoch) const {
        if(epoch!=generation||!mixed||!world_cache)return {};
        PackedFloat64Array out;
        if(out.resize(4)!=OK)return {};
        for(int i=0;i<4;++i)out.set(i,static_cast<double>(world_cache->stats[i]));
        return out;
    }
    // Same six-field header; valid budget failure commits motion/refit.
    // Invalid input preserves both sides. Unexpected refit failure
    // invalidates world cache. No world result is a contact witness.
    PackedFloat64Array world_cached_candidates(int64_t epoch,const PackedFloat64Array& a,const PackedFloat64Array& b,
                                               int64_t pair_limit,int64_t visit_limit){
        if(epoch!=generation||!mixed||!world_cache||pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        auto& w=*world_cache;bridge_world::Stage sa,sb;
        if(!bridge_world::stage(mixed->a,w.a,a,sa)||!bridge_world::stage(mixed->b,w.b,b,sb))return {};
        int64_t n=static_cast<int64_t>(w.a.boxes.size()+w.b.boxes.size());
        int64_t work=(sa.changed?static_cast<int64_t>(w.a.boxes.size()):0)+(sb.changed?static_cast<int64_t>(w.b.boxes.size()):0);
        int64_t sides=static_cast<int64_t>(sa.changed)+static_cast<int64_t>(sb.changed);
        if(!bridge_world::publish(w.a,sa)||!bridge_world::publish(w.b,sb)){world_cache.reset();return {};}
        w.stats={sides,2-sides,work,n-work};
        auto r=w.a.forest->candidates(*w.b.forest,static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit));
        if(r.status!=::COMPLETE&&!r.pairs.empty()){world_cache.reset();return {};}
        PackedFloat64Array out;
        if(out.resize(6+2*r.pairs.size())!=OK)return {};
        double* d=out.ptrw();
        d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;d[5]=r.pairs.size();
        size_t k=6;
        for(const ::Pair& p:r.pairs){d[k++]=p.first;d[k++]=w.a.boxes.size()+p.second;}
        return out;
    }
    // Last accepted query: computed components, reused components,
    // computed triangles, reused triangles. No change on invalid input.
    PackedFloat64Array forest_cache_stats(int64_t epoch) const {
        if(epoch!=generation||!hierarchy||!hierarchy->has_stats)return {};
        PackedFloat64Array out;
        if(out.resize(4)!=OK)return {};
        for(int i=0;i<4;++i)out.set(i,static_cast<double>(hierarchy->stats[i]));
        return out;
    }
    // Partition the snapshot into two sides, each with contiguous component
    // ranges. Failed configuration leaves the previous hierarchy untouched.
    bool configure_forest(int64_t epoch,const PackedFloat64Array& a,const PackedFloat64Array& b) {
        if(epoch!=generation||geometry.empty())return false;
        bridge_forest::PairState next;size_t offset=0;
        if(!bridge_forest::build_side(geometry,offset,a,next.a)||
           !bridge_forest::build_side(geometry,offset,b,next.b)||offset!=geometry.size())return false;
        hierarchy=std::move(next);return true;
    }
    // Header: status,total,culled,checks,visits,changed,reused,top_changed_count,pair_count.
    // Nonempty output with status BUDGET_EXCEEDED contains no pairs.
    // Invalid input returns empty without changing bounds. Unexpected refit
    // failure invalidates the hierarchy, never exposes partially updated bounds.
    PackedFloat64Array forest_candidates(int64_t epoch,const PackedFloat64Array& a,
        const PackedFloat64Array& b,int64_t pair_limit,int64_t visit_limit) {
        if(epoch!=generation||!hierarchy||pair_limit<1||pair_limit>1000000||visit_limit<1||visit_limit>max_visits)return {};
        auto& h=*hierarchy;
        bridge_forest::Stage aa,bb;
        if(!bridge_forest::stage_bounds(geometry,h.a,a,aa)||!bridge_forest::stage_bounds(geometry,h.b,b,bb))return {};
        apex_multi::Forest::Update sa,sb;
        if(!bridge_forest::publish(h.a,aa,sa)||!bridge_forest::publish(h.b,bb,sb)){hierarchy.reset();return {};}
        h.stats={static_cast<int64_t>(aa.changes.size()+bb.changes.size()),
                 static_cast<int64_t>(h.a.components.size()+h.b.components.size()-aa.changes.size()-bb.changes.size()),
                 aa.computed+bb.computed,aa.reused+bb.reused};
        h.has_stats=true;
        auto r=h.a.forest->candidates(*h.b.forest,static_cast<int>(pair_limit),static_cast<uint64_t>(visit_limit));
        if(r.status!=::COMPLETE&& !r.pairs.empty()){hierarchy.reset();return {};}
        PackedFloat64Array out;
        if(out.resize(bridge_forest::header_size+2*r.pairs.size())!=OK)return {};
        double* d=out.ptrw();
        d[0]=static_cast<int>(r.status);d[1]=r.total;d[2]=r.culled;d[3]=r.checks;d[4]=r.visits;
        d[5]=sa.changed+sb.changed;d[6]=sa.reused+sb.reused;
        d[7]=static_cast<int>(sa.top_changed)+static_cast<int>(sb.top_changed);d[8]=r.pairs.size();
        size_t k=bridge_forest::header_size;
        for(const ::Pair& p:r.pairs){d[k++]=p.first;d[k++]=h.a.count+p.second;}
        return out;
    }
    PackedFloat64Array binary64_roundtrip(const PackedFloat64Array& x) const {
        if(x.size()>max_rows)return {};
        PackedFloat64Array out;
        if(out.resize(x.size())!=OK)return {};
        for(int64_t i=0;i<x.size();++i)out.set(i,x[i]);
        return out;
    }
    PackedFloat64Array sweep_batch(const PackedFloat64Array& rows) const {
        const int64_t count=rows.size();
        if(count<=0||count%input_stride||count/input_stride>max_rows)return {};
        PackedFloat64Array out;
        if(out.resize(count/input_stride*output_stride)!=OK)return {};
        const double* data=rows.ptr();
        double* dest=out.ptrw();
        for(int64_t i=0;i<count/input_stride;++i)encode(solve(data+i*input_stride),dest+i*output_stride);
        return out;
    }
};
static void init(ModuleInitializationLevel level) {
    if(level==MODULE_INITIALIZATION_LEVEL_SCENE)GDREGISTER_CLASS(ApexCcdBridge);
}
static void deinit(ModuleInitializationLevel) {}
extern "C" GDExtensionBool GDE_EXPORT apex_ccd_init(
    GDExtensionInterfaceGetProcAddress get_proc,GDExtensionClassLibraryPtr lib,
    GDExtensionInitialization* initialization) {
    GDExtensionBinding::InitObject obj(get_proc,lib,initialization);
    obj.register_initializer(init);obj.register_terminator(deinit);
    obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return obj.init();
}
#endif
