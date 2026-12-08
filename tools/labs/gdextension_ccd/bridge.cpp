// GDE-01: binary64, bounded, read-only CCD batch bridge. No game authority.
// Input row: 18 triangle coordinates, 15 motion values (o,v,acc,wa,wb),
// duration, begin. Output row: status, lower time, upper time, witness, nodes.
// Units and status semantics are identical to the existing C++ sweep.
#define APEX_CCD_NO_MAIN
#include "../../native_sat_30651/ccd.cpp"
static_assert(sizeof(double)==8 && std::numeric_limits<double>::is_iec559,
              "binary64 required");
constexpr int input_stride=35,output_stride=5,max_rows=4096;
static T decode_triangle(const double* a) {
    T t{};int k=0;
    for(V& v:t)for(double& x:v)x=a[k++];
    return t;
}
static Hit solve_motion(const T& a,const T& b,const double* m) {
    SweepRow q{};q.motion.a=a;q.motion.b=b;int k=0;
    for(V* v:{&q.motion.o,&q.motion.v,&q.motion.acc,&q.motion.wa,&q.motion.wb})
        for(double& x:*v)x=m[k++];
    q.duration=m[k++];q.begin=m[k++];
    return sweep(q);
}
static Hit solve(const double* a) {
    return solve_motion(decode_triangle(a),decode_triangle(a+9),a+18);
}
static void encode(const Hit& h,double* d) {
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
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
using namespace godot;
// GEO-01: per-instance immutable snapshot, explicit generation, original
// coordinates and ordinal triangle identities. No deduplication or LOD.
// This is triangle storage, not yet a persistent BVH or vehicle pose store.
constexpr int indexed_stride=19,max_triangles=65536;
class ApexCcdBridge : public RefCounted {
    GDCLASS(ApexCcdBridge,RefCounted)
    std::vector<T> geometry;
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
        return ++generation;
    }
    bool clear_geometry(int64_t epoch) {
        if(epoch!=generation||geometry.empty()||!can_advance())return false;
        std::vector<T>().swap(geometry);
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
